// SPDX-License-Identifier: GPL-2.0-or-later

// What a walking machine sounds like, made while it runs from what it does. No recordings.
//
//	s := machine_sound.make(rate)
//	machine_sound.step(&s, machine_sound.hear(&report, &design))      // for each step of the world
//	machine_sound.render(&s, {.Left = a, .Right = b, .Body = c})      // as many samples as are wanted now, any number of them
//
// What a step brings is in the very next sample. Until the next step it goes on as it is, so there is never a gap: a picture without
// a step needs no care. Each place is its own sound, mono, 16 bits: `sound.raw` of the mixer takes it as a running stream and puts it where
// it is. The same calls give the same samples on every system, so nothing here calls the system's sine or exponential.
package machine_sound

import "core:math"
import "../walker"

FULL_PUSH :: 5000         // newton: about the weight of the machine
MOTOR_NOTE :: [walker.Joint][2]f32{.Sideways = {95, 520}, .Turn = {120, 610}, .Forward = {105, 700}, .Slide = {150, 640}, .Knee = {110, 680}, .Hock = {170, 780}, .Tip = {200, 860}, .Ankle = {210, 900}}      // hertz when it begins to turn, and how much more at full speed

Place :: enum u8 {Left, Right, Body}

Sound :: struct {
	rate:   f32,
	seed:   u32,
	begun:  bool,
	is:     Heard,                     // the last step
	legs:   [walker.LEGS]Leg_Sound,
	pumps:  Level,                     // the compressor
	valves: Level,                     // oil through the valves
	beat:   f32,                       // its turn, 0 to 1
	breath: Filter,
	slow:   [Place]f32,                // what is taken off, so that the sound stays around 0
}

// Something that rings after a push: y = turn * y1 - keep * y2 + gain * push.
@(private)
Mode :: struct {turn, keep, gain, y1, y2: f32}
@(private)
Filter :: struct {low, band: f32}
// Goes to its new value within the next samples, at most this many.
@(private)
Level :: struct {is, to, more: f32, left: int}
QUICK :: 96

@(private)
Leg_Sound :: struct {
	motors:      [walker.Joint]Motor_Sound,
	// The foot.
	rings:       [6]Mode,
	hit:         f32,              // how strong the push on them is
	at, long:    int,              // samples since it began, and how many it has
	hiss, fades: f32,              // noise of the landing
	grain:       [3]Mode,          // stones, or bubbles
	grains:      f32,              // how many a sample, and how large
	grain_size:  f32,
	scrub:       Level,
	rub:         Filter,
	squelch:     Filter,
	wet, opens:  f32,              // how much of the squelch there is, and its pitch, hertz
	// The rest.
	click:       [3]Mode,
	knock:       f32,
	teeth:       f32,              // how many a sample the lock slips over
	breath, air: Filter,
	flows:       Level,
	out:         bool,
	fills:       Level,
	spring:      Level,
	groan:       Level,
	pitch:       Level,
	note:        f32,              // turn of the spring's note, 0 to 1
}
@(private)
Motor_Sound :: struct {loud, pitch: Level, turn, before: f32}

make :: proc "contextless" (rate: int) -> (s: Sound) {
	s.rate, s.seed = f32(rate), 0x9e3779b9
	for &leg in s.legs {
		tune(&s, &leg.click[0], 1450, 0.012, 0.5)
		tune(&s, &leg.click[1], 2730, 0.008, 0.6)
		tune(&s, &leg.click[2], 4600, 0.004, 0.4)
	}
	return
}

// The machine has made a step.
step :: proc "contextless" (s: ^Sound, h: Heard) {
	STEPS :: 60
	if !s.begun do s.begun, s.is = true, h
	for &leg, i in s.legs {
		was, is := s.is.legs[i], h.legs[i]
		notes := MOTOR_NOTE
		for &m, joint in leg.motors {
			// The control shakes a motor that only holds, a little and with each step: the mean of two has none of it.
			speed := (is.motors[joint].speed + m.before) / 2
			m.before = is.motors[joint].speed
			note := notes[joint] * (0.985 if i == 1 else 1)      // no two legs are quite the same
			go(&m.loud, 0.19 * max(speed - 0.06, 0) * (0.2 + is.motors[joint].load))
			go(&m.pitch, (note[0] + note[1] * speed) / s.rate)
		}

		rises := max(is.push - was.push, 0) / FULL_PUSH
		if is.landed && is.hit > 0.05 {
			// Both count: how fast it comes, and how much comes with it.
			land(s, &leg, is.ground, min(0.55 * is.hit + 0.5 * is.push / FULL_PUSH, 3))
		}
		if was.push > 0 && is.push <= 0 {
			// In the air it is quiet. Wet earth holds the foot, and lets go with a smack.
			leg.fades = fade(s, 0.004)
			if is.ground == .Wet || was.ground == .Wet do leg.wet, leg.opens, leg.fades = max(leg.wet, 0.16), 500, fade(s, 0.03)
		}
		// Stones move while more weight comes on them, and when the foot slides.
		slides := is.slips * min(is.push / FULL_PUSH, 1)
		leg.grains, leg.grain_size = 0, 0.10
		#partial switch is.ground {
		case .Gravel: leg.grains, leg.grain_size = min(rises * 2600 + slides * 1500, 900) / s.rate, 0.10 + 0.25 * min(rises + slides, 1)
		case .Wet:    leg.grains = min(rises * 160 + slides * 60, 60) / s.rate
		}
		go(&leg.scrub, 0.35 * slides)

		if was.locked != is.locked do leg.knock = 0.30 if is.locked else 0.14
		leg.teeth = min(is.gives / 10, 400) / s.rate
		// Out is what one hears. In it goes softly.
		leg.out = is.breath < 0
		go(&leg.flows, airy(is.breath) * (1 if leg.out else 0.15))
		go(&leg.fills, 1.6 * airy(is.fill))
		// The spring: a low note while it is pressed or let go, that rises as it gets short. Near its end it groans.
		moves := min(abs(is.pressed - was.pressed) * STEPS / 5, 1)
		go(&leg.spring, 0.05 * is.pressed * moves)
		go(&leg.groan, 0.22 * max(is.pressed - 0.6, 0) / 0.4 * moves)
		go(&leg.pitch, (85 + 95 * is.pressed) / s.rate)
	}
	go(&s.pumps, min(h.compressor / 3000, 1))
	go(&s.valves, clamp(h.oil / 0.5, 0, 1))
	s.is = h
}

// The places' slices are equally long.
render :: proc "contextless" (s: ^Sound, out: [Place][]i16) {
	BLOCK :: 512
	mix: [BLOCK]f32
	for from := 0; from < len(out[.Body]); from += BLOCK {
		n := min(BLOCK, len(out[.Body]) - from)
		block := mix[:n]
		for &leg, i in s.legs {
			for &x in block do x = 0
			sound_of(s, &leg, s.is.legs[i].ground, block)
			finish(s, Place(i), block, out[Place(i)][from:])
		}
		// Oil hisses and whines in proportion to metered travel. A
		// closed valve makes no sound even if it is holding a load.
		if s.is.no_air {
			start(&s.valves, n)
			for &x in block {
				l := next(&s.valves)
				s.beat += (95 + 85*l) / s.rate
				if s.beat >= 1 do s.beat -= 1
				x = l * (0.028 * wave(s.beat) + 0.046 * band(&s.breath, noise(s), bend(960/s.rate), 0.65))
			}
			finish(s, .Body, block, out[.Body][from:])
			continue
		}
		// The compressor: puffs of a small piston. Without work it only leaks a little, slowly up and down.
		low := bend(420 / s.rate)
		start(&s.pumps, n)
		for &x in block {
			l := next(&s.pumps)
			s.beat += (0.35 + 10.5 * l) / s.rate
			if s.beat >= 1 do s.beat -= 1
			puff := 4 * s.beat * (1 - s.beat)
			x = (0.004 + 0.034 * l) * (0.3 + 0.7 * puff * puff) * band(&s.breath, noise(s), low, 0.9) + 0.012 * l * wave(5 * s.beat)
		}
		finish(s, .Body, block, out[.Body][from:])
	}
}

@(private = "file")
sound_of :: proc "contextless" (s: ^Sound, leg: ^Leg_Sound, ground: Ground, block: []f32) {
	for &m in leg.motors {
		start(&m.loud, len(block))
		start(&m.pitch, len(block))
		if m.loud.is == 0 && m.loud.to == 0 {
			m.pitch.is, m.pitch.left = m.pitch.to, 0
			continue
		}
		for &x in block {
			m.turn += next(&m.pitch)
			if m.turn >= 1 do m.turn -= 1
			// The coil, and the teeth of the gear over it.
			x += next(&m.loud) * (wave(m.turn) + 0.45 * wave(2 * m.turn) + 0.22 * wave(5 * m.turn) + 0.12 * wave(9 * m.turn))
		}
	}
	for l in ([?]^Level{&leg.flows, &leg.fills, &leg.spring, &leg.groan, &leg.pitch, &leg.scrub}) do start(l, len(block))
	// Out is lower and rounder than in.
	breath_high, air_high := bend((620 if leg.out else 1250) / s.rate), bend(3400 / s.rate)
	rub_high := bend((1500 if ground == .Hard else 2300 if ground == .Gravel else 480) / s.rate)
	for &x in block {
		x += next(&leg.flows) * band(&leg.breath, noise(s), breath_high, 0.9)
		if leg.fills.is != 0 || leg.fills.to != 0 do x += next(&leg.fills) * band(&leg.air, noise(s), air_high, 0.6)

		leg.note += next(&leg.pitch)
		if leg.note >= 1 do leg.note -= 1
		x += next(&leg.spring) * (wave(leg.note) + 0.3 * wave(3 * leg.note))
		if leg.groan.is != 0 || leg.groan.to != 0 do x += next(&leg.groan) * (wave(2 * leg.note) + 0.6 * wave(5 * leg.note) + 0.4 * wave(7 * leg.note))

		// The lock, and the teeth it slips over.
		push := leg.knock
		leg.knock = 0
		if leg.teeth > 0 && chance(s) < leg.teeth do push += 0.5 + 0.5 * chance(s)
		for &mode in leg.click do x += ring(&mode, push)

		push = 0
		if leg.at < leg.long {
			p := f32(leg.at) / f32(leg.long)
			push = leg.hit * 4 * p * (1 - p) * (0.75 + 0.25 * noise(s))
			leg.at += 1
		}
		for &mode in leg.rings do x += ring(&mode, push)
		if leg.grains > 0 && chance(s) < leg.grains {
			grain := &leg.grain[int(chance(s) * 3)]
			stone := chance(s)
			if ground == .Gravel do tune(s, grain, 1100 + 4200 * stone, 0.0035 - 0.002 * stone, 1)
			else do tune(s, grain, 380 + 700 * stone, 0.014, 1)
			grain.y1 += leg.grain_size * (0.3 + 0.7 * chance(s)) * grain.gain
		}
		for &mode in leg.grain do x += ring(&mode, 0)
		rough := noise(s)
		x += (next(&leg.scrub) + leg.hiss) * band(&leg.rub, rough, rub_high, 0.8)
		leg.hiss *= leg.fades
		if leg.wet > 1e-5 {
			x += leg.wet * band(&leg.squelch, rough, bend(leg.opens / s.rate), 0.25)
			leg.opens += (1150 - leg.opens) * 9 / s.rate
			leg.wet *= leg.fades
		}
	}
}

@(private = "file")
finish :: proc "contextless" (s: ^Sound, place: Place, block: []f32, out: []i16) {
	slow := &s.slow[place]
	for x, i in block {
		slow^ += (x - slow^) * 100 / s.rate
		out[i] = i16(32000 * soft(1.25 * (x - slow^)))
	}
}

@(private = "file")
Ring :: struct {hertz, seconds, loud: f32}
@(private = "file")
land :: proc "contextless" (s: ^Sound, foot: ^Leg_Sound, ground: Ground, hard: f32) {
	RINGS :: [Ground][6]Ring {
		.Hard   = {{72, 0.090, 1.0}, {158, 0.060, 0.85}, {415, 0.045, 0.45}, {985, 0.034, 0.30}, {1740, 0.022, 0.22}, {2910, 0.012, 0.16}},
		.Gravel = {{78, 0.055, 0.8}, {140, 0.035, 0.55}, {290, 0.018, 0.25}, {0, 0, 0}, {0, 0, 0}, {0, 0, 0}},
		.Wet    = {{60, 0.075, 0.9}, {112, 0.050, 0.70}, {205, 0.030, 0.25}, {0, 0, 0}, {0, 0, 0}, {0, 0, 0}},
	}
	PUSHES :: [Ground]f32{.Hard = 0.0022, .Gravel = 0.007, .Wet = 0.013}        // seconds
	HISSES :: [Ground][2]f32{.Hard = {0.10, 0.018}, .Gravel = {0.42, 0.070}, .Wet = {0.10, 0.060}}
	rings, pushes, hisses := RINGS, PUSHES, HISSES
	more := min(hard, 2)
	for r, i in rings[ground] {
		// A heavy step is lower and rings longer, a light one is mostly its high part.
		high := f32(i) / 5
		loud := r.loud * ((1 - high) * min(0.35 + 0.65 * more, 1.5) + high)
		if r.hertz > 0 do tune(s, &foot.rings[i], r.hertz * (1.18 - 0.18 * more), r.seconds * (0.7 + 0.4 * more), loud)
		else do foot.rings[i].gain = 0
	}
	foot.at, foot.long = 0, max(int(pushes[ground] * (1.4 - 0.3 * more) * s.rate), 4)
	// The push is as long as it is: the same strength in all.
	foot.hit = 0.85 * hard * (0.5 + 0.5 * min(hard, 1)) * 1.5 / f32(foot.long)
	foot.hiss = max(foot.hiss, hisses[ground][0] * min(hard, 1.5))
	foot.fades = fade(s, hisses[ground][1] * (0.7 + 0.4 * more))
	if ground == .Wet do foot.wet, foot.opens = 0.34 * min(hard, 1.5), 240
}

// ---- Small parts

@(private = "file")
go :: proc "contextless" (l: ^Level, to: f32) {l.to, l.left = to, QUICK}
// As quick as the samples that are wanted now allow, or it would be late when they are few.
@(private = "file")
start :: proc "contextless" (l: ^Level, n: int) {
	if l.left == 0 do return
	l.left = min(l.left, max(n, 16))
	l.more = (l.to - l.is) / f32(l.left)
}
@(private = "file")
next :: #force_inline proc "contextless" (l: ^Level) -> f32 {
	if l.left == 0 do return l.is
	l.left -= 1
	l.is = l.to if l.left == 0 else l.is + l.more
	return l.is
}

@(private = "file")
fade :: proc "contextless" (s: ^Sound, seconds: f32) -> f32 {return 1 - 1 / max(seconds * s.rate, 2)}

@(private = "file")
airy :: proc "contextless" (watts: f32) -> f32 {
	part := min(abs(watts) / 2500, 4)
	return 0.075 * part * (0.4 + 0.6 * math.sqrt(part))
}

// What was ringing goes on ringing, in the new way.
@(private = "file")
tune :: proc "contextless" (s: ^Sound, m: ^Mode, hertz, seconds, loud: f32) {
	if hertz * 2.2 > s.rate {
		m.gain = 0
		return
	}
	keep := fade(s, seconds)
	turn := hertz / s.rate
	m.turn, m.keep, m.gain = 2 * keep * wave(turn + 0.25 - (1 if turn >= 0.75 else 0)), keep * keep, loud * wave(turn)
}
@(private = "file")
ring :: #force_inline proc "contextless" (m: ^Mode, push: f32) -> f32 {
	y := m.turn * m.y1 - m.keep * m.y2 + m.gain * push
	if abs(y) < 1e-9 do y = 0        // the smallest numbers are slow
	m.y1, m.y2 = y, m.y1
	return y
}

// For `band`, from hertz / rate.
@(private = "file")
bend :: proc "contextless" (part: f32) -> f32 {return 2 * wave(min(part, 0.16) / 2)}
// What lies around a pitch. Less `wide` is closer to a note.
@(private = "file")
band :: #force_inline proc "contextless" (f: ^Filter, x, high, wide: f32) -> f32 {
	f.low += high * f.band
	f.band += high * (x - f.low - wide * f.band)
	return f.band
}

// A sine: `turn` 1 is once around, and any number from 0 on will do.
@(private)
wave :: #force_inline proc "contextless" (turn: f32) -> f32 {
	x := turn - f32(i32(turn))
	x = 2 * x if x < 0.5 else 2 * x - 2          // -1 to 1
	y := 4 * x * (1 - abs(x))
	return y * (0.775 + 0.225 * abs(y))
}
@(private = "file")
noise :: #force_inline proc "contextless" (s: ^Sound) -> f32 {return 2 * chance(s) - 1}
@(private = "file")
chance :: #force_inline proc "contextless" (s: ^Sound) -> f32 {
	s.seed ~= s.seed << 13
	s.seed ~= s.seed >> 17
	s.seed ~= s.seed << 5
	return f32(s.seed >> 8) / (1 << 24)
}
// Straight up to 0.6, then ever flatter, and never 1.
@(private = "file")
soft :: proc "contextless" (x: f32) -> f32 {
	over := (abs(x) - 0.6) / 0.4
	if over <= 0 do return x
	y := 0.6 + 0.4 * over / (1 + over)
	return y if x > 0 else -y
}
